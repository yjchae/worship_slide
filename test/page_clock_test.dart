import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:worship_slides/src/features/praise/domain/export_style.dart';
import 'package:worship_slides/src/features/praise/domain/page_clock.dart';
import 'package:worship_slides/src/features/praise/domain/page_element.dart';
import 'package:worship_slides/src/features/praise/domain/slide_background.dart';
import 'package:worship_slides/src/features/praise/presentation/page_canvas.dart';
import 'package:worship_slides/src/features/praise/presentation/page_clock_view.dart';
import 'package:worship_slides/src/features/praise/presentation/page_editor_dialog.dart';
import 'package:worship_slides/src/features/praise/presentation/page_timer_bar.dart';
import 'package:worship_slides/src/features/praise/presentation/praise_home_page.dart'
    show clockPageImage;
import 'package:worship_slides/src/features/praise/presentation/slide_backdrop.dart';
import 'package:worship_slides/src/features/praise/presentation/slide_page_data.dart';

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

PageClockElement _clock(PageClockSpec spec, {int appear = 0}) =>
    PageClockElement(
      id: 'c',
      rect: const Rect.fromLTWH(0.25, 0.4, 0.5, 0.2),
      spec: spec,
      appear: appear,
    );

Future<ValueNotifier<PageEditorResult?>> _open(
  WidgetTester tester,
  List<PageElement> elements,
) async {
  tester.view.physicalSize = const Size(1600, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final result = ValueNotifier<PageEditorResult?>(null);
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async =>
              result.value = await showDialog<PageEditorResult>(
                context: context,
                builder: (_) => PageEditorDialog(
                  elements: elements,
                  background: const SlideBackground(color: Colors.black),
                  style: _style,
                  compose: (_, _) async => '/tmp/render.png',
                  readClipboardImage: () async => null,
                ),
              ),
          child: const Text('열기'),
        ),
      ),
    ),
  );
  await tester.tap(find.text('열기'));
  await tester.pumpAndSettle();
  return result;
}

void main() {
  group('보일 글', () {
    final at = DateTime(2026, 1, 4, 13, 5, 9);
    String text(PageClockSpec s, [Duration elapsed = Duration.zero]) =>
        s.text(at, elapsed);

    test('시계: 초·12시간제', () {
      expect(text(const PageClockSpec()), '13:05');
      expect(text(const PageClockSpec(showSeconds: true)), '13:05:09');
      expect(text(const PageClockSpec(hour12: true)), '오후 1:05');
      expect(
        const PageClockSpec(hour12: true).text(DateTime(2026), Duration.zero),
        '오전 12:00',
      );
    });

    test('카운트다운은 올림, 끝나면 00:00', () {
      const s = PageClockSpec(kind: PageClockKind.countdown, duration: 90);
      expect(text(s), '01:30');
      expect(text(s, const Duration(milliseconds: 500)), '01:30');
      expect(text(s, const Duration(seconds: 31)), '00:59');
      expect(text(s, const Duration(seconds: 100)), '00:00');
      expect(text(s.copyWith(duration: 3600)), '1:00:00');
    });

    test('스톱워치는 내림', () {
      const s = PageClockSpec(kind: PageClockKind.countup);
      expect(text(s, const Duration(milliseconds: 61900)), '01:01');
    });

    test('시각까지: 지난 시각은 00:00, 자정을 넘기는 것은 센다', () {
      const s = PageClockSpec(kind: PageClockKind.until);
      expect(text(s.copyWith(target: 13 * 60 + 30)), '24:51');
      expect(text(s.copyWith(target: 13 * 60)), '00:00');
      expect(
        s.copyWith(target: 0).text(DateTime(2026, 1, 1, 23, 50), Duration.zero),
        '10:00',
      );
    });
  });

  group('요소 JSON', () {
    test('왕복', () {
      for (final kind in PageClockKind.values) {
        final e = _clock(
          PageClockSpec(
            kind: kind,
            showSeconds: true,
            hour12: true,
            duration: kind == PageClockKind.countdown ? 77 : 300,
            target: kind == PageClockKind.until ? 555 : 660,
          ),
          appear: 2,
        ).copyWith(rot: 30);
        final json = jsonDecode(jsonEncode(e.toJson())) as Map;
        final back = PageElement.fromJson(json.cast())! as PageClockElement;
        expect(back.toJson(), e.toJson());
        expect(back.spec, e.spec);
        expect(back.appear, 2);
      }
    });

    test('모르는 종류는 그대로 보존한다', () {
      final json = {
        ..._clock(const PageClockSpec()).toJson(),
        'clock': 'moon_phase',
      };
      final e = PageElement.fromJson(json)!;
      expect(e, isA<PageUnknownElement>());
      expect(e.toJson(), json);
    });
  });

  test('타이머: 처음 나갈 때 시작하고, 멈춤·계속·처음부터', () {
    var now = DateTime(2026);
    void pass(int s) => now = now.add(Duration(seconds: s));
    final t = PageTimers(now: () => now);
    expect(t.elapsed('a'), Duration.zero);
    t.ensureStarted(['a']);
    pass(10);
    t.ensureStarted(['a']); // 다시 와도 이어서
    expect(t.elapsed('a').inSeconds, 10);
    t.setRunning(['a'], false);
    pass(5);
    expect(t.elapsed('a').inSeconds, 10);
    t.restart(['a']); // 멈춘 채로 0
    pass(5);
    expect(t.elapsed('a'), Duration.zero);
    t.setRunning(['a'], true);
    pass(3);
    expect(t.elapsed('a').inSeconds, 3);
    t.clear();
    expect(t['a'], isNull);
  });

  test('굽는 그림에서는 빠지고, 시계만 있는 단계도 센다', () {
    const text = PageTextElement(
      id: 't',
      rect: Rect.fromLTWH(0, 0, 1, 0.3),
      text: '광고',
    );
    final all = <PageElement>[text, _clock(const PageClockSpec(), appear: 1)];
    expect(bakedElements(all).map((e) => e.id), ['t']);
    expect(pageStepCount(all), 2);
  });

  test('시계만 얹는 레이어: 영상 없음, 시계가 없는 페이지로 넘어가면 지운다', () {
    final clock = {
      ..._clock(const PageClockSpec()).spec.toJson(),
      'atlas': '/tmp/a b/ov_c_1.png',
    };
    const base = SlideBackdrop(videoPath: null, dim: 0);
    final json = base
        .withOverlay('/tmp/a b/ov_1.png', clocks: [clock])
        .toPageJson(_style, windows: true);
    expect(json['key'], 'clock');
    expect(json['source'], '');
    expect(json['fade_out'], 0.0);
    expect(json['overlay_js'], contains('https://overlay.worship/ov_c_1.png'));
    expect(json['html'], contains('https://overlay.worship/ov_c_1.png'));
    final plain = base
        .withOverlay('/tmp/ov_2.png')
        .toPageJson(_style, windows: true);
    expect(plain['overlay_js'], isNot(contains('clocks')));
  });

  testWidgets('배경 영상이 없어진 시계 페이지: 배경 그림까지 구운 그림을 레이어에 깐다', (tester) async {
    await tester.runAsync(() async {
      final dir = await Directory.systemTemp.createTemp('clock_page');
      addTearDown(() => dir.delete(recursive: true));
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      messenger.setMockMethodCallHandler(channel, (_) async => dir.path);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      Future<String> png(String name, Color color) async {
        final recorder = ui.PictureRecorder();
        Canvas(recorder).drawColor(color, BlendMode.src);
        final image = await recorder.endRecording().toImage(16, 9);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        final file = File('${dir.path}/$name');
        file.writeAsBytesSync(bytes!.buffer.asUint8List());
        return file.path;
      }

      final clear = await png('page.png', const Color(0x00000000));
      SlidePageData page(ExportStyle style) => SlidePageData(
        mainText: '',
        englishText: '',
        isBible: false,
        pageIndex: 0,
        totalPages: 1,
        style: style,
        imagePath: clear,
      );
      expect(await clockPageImage(page(_style)), clear);
      final red = await png('bg.png', const Color(0xFFFF0000));
      final baked = await clockPageImage(
        page(_style.copyWith(backgroundImagePath: red)),
      );
      final codec = await ui.instantiateImageCodec(
        File(baked).readAsBytesSync(),
      );
      final image = (await codec.getNextFrame()).image;
      final rgba = (await image.toByteData())!.buffer.asUint8List();
      final mid = (540 * 1920 + 960) * 4;
      expect(rgba.sublist(mid, mid + 4), [255, 0, 0, 255]);

      // 못 구우면(저장 폴더를 못 찾음) 던지지 않고 원래 그림 — 발표가 끊기지 않게.
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => throw PlatformException(code: 'no_dir'),
      );
      final blue = await png('bg2.png', const Color(0xFF0000FF));
      expect(
        await clockPageImage(page(_style.copyWith(backgroundImagePath: blue))),
        clear,
      );
    });
  });

  testWidgets('발표 보기 타이머 줄: 타이머마다 따로 멈춤·처음부터', (tester) async {
    final timers = PageTimers()..ensureStarted(['a', 'b']);
    addTearDown(timers.dispose);
    const spec = PageClockSpec(kind: PageClockKind.countdown, duration: 60);
    var changed = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PageTimerBar(
            clocks: [
              for (final key in ['a', 'b'])
                (element: _clock(spec), key: key, timers: timers),
            ],
            timers: timers,
            onChanged: () => changed++,
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('카운트다운 2 멈춤'));
    await tester.pump();
    expect(timers['a']!.isRunning, isTrue);
    expect(timers['b']!.isRunning, isFalse);
    await tester.tap(find.byTooltip('카운트다운 2 처음부터'));
    await tester.pump(const Duration(milliseconds: 250));
    expect(timers.elapsed('b'), Duration.zero);
    await tester.tap(find.byTooltip('카운트다운 2 계속'));
    await tester.pump();
    expect(timers['b']!.isRunning, isTrue);
    expect(changed, 3);
  });

  test('여러 개 넣으면 겹치지 않고 디자인·글꼴을 이어받는다', () {
    final all = <PageElement>[];
    for (var i = 0; i < 4; i++) {
      var c = newClock(all, PageClockKind.values[i]);
      if (i == 0) {
        c = c.copyWith(
          spec: c.spec.copyWith(design: PageClockDesign.cards),
          look: c.look.copyWith(fontSize: 50),
        );
      }
      for (final e in all) {
        expect(
          e.rect.deflate(0.001).overlaps(c.rect.deflate(0.001)),
          i == 3,
          reason: '세로로 셋까지 들어간다',
        );
        if (i == 3) break;
      }
      expect((c.rect.left >= 0, c.rect.bottom <= 1), (true, true));
      expect(c.spec.design, PageClockDesign.cards);
      expect(c.look.fontSize, 50);
      all.add(c);
    }
    expect(all.map((e) => e.id).toSet(), hasLength(4));
  });

  test('아날로그 시계: 정사각형으로 넣고, 디지털·타이머와 섞여도 안 겹친다', () {
    final a = newClock(const [], PageClockKind.clock, analog: true);
    expect(a.spec.design, PageClockDesign.face);
    expect(a.spec.label, '아날로그 시계');
    expect(a.spec.showSeconds, isTrue);
    expect(a.rect.height * 1080, closeTo(a.rect.width * 1920, 0.01));

    final digital = newClock([a], PageClockKind.clock);
    expect(digital.spec.design, PageClockDesign.plain);
    final again = newClock([a], PageClockKind.clock, analog: true);
    expect(again.rect.deflate(0.001).overlaps(a.rect.deflate(0.001)), isFalse);
    expect(again.rect.right, lessThanOrEqualTo(1));

    // 원판 타이머 다음에 넣어도 디지털은 디지털, 아날로그는 아날로그.
    final dial = a.copyWith(
      spec: a.spec.copyWith(kind: PageClockKind.countdown),
    );
    expect(newClock([dial], PageClockKind.clock).spec.isAnalog, isFalse);
    expect(
      newClock([dial], PageClockKind.clock, analog: true).spec.isAnalog,
      isTrue,
    );

    // 타이머에는 숫자판이 없다 — 남은 만큼 찬 원판으로.
    final timer = newClock([a], PageClockKind.countdown);
    expect(timer.spec.design, PageClockDesign.dial);
    expect(PageClockSpec.fromJson(a.spec.toJson()), a.spec);
  });

  test('둥근 디자인으로 바꾸면 납작한 상자를 키운다', () {
    final e = _clock(const PageClockSpec());
    final ring = withClockSpec(
      e,
      e.spec.copyWith(design: PageClockDesign.ring),
    );
    expect(ring.rect.height * 1080, closeTo(ring.rect.width * 1920, 0.01));
    expect(ring.rect.center.dx, closeTo(e.rect.center.dx, 1e-9));
    expect(withClockSpec(e, e.spec.copyWith(showSeconds: true)).rect, e.rect);
  });

  test('디자인·꾸밈 색 JSON, 디자인을 바꾸면 기본색으로', () {
    const c = Color(0xFF22C55E);
    final s = const PageClockSpec().copyWith(
      design: PageClockDesign.panel,
      accent: c,
    );
    expect(PageClockSpec.fromJson(s.toJson()), s);
    expect(s.copyWith(hour12: true).accent, c);
    expect(s.copyWith(resetAccent: true).accent, isNull);
    expect(
      s.copyWith(design: PageClockDesign.ring).effectiveAccent,
      PageClockDesign.ring.defaultAccent,
    );
    expect(
      PageClockSpec.fromJson({'clock': 'clock', 'design': 'hologram'})!.design,
      PageClockDesign.plain,
    );
  });

  test('각 디자인의 저장·복원 및 아날로그 디자인의 타이머 전환', () {
    for (final design in PageClockDesign.values) {
      final clock = PageClockSpec(design: design);
      final restored = PageClockSpec.fromJson(clock.toJson())!;
      expect(restored, clock);
      expect(restored.isAnalog, design.hasHands);
      expect(
        restored.copyWith(kind: PageClockKind.countdown).design,
        design.clockOnly ? PageClockDesign.dial : design,
      );
    }
  });

  testWidgets('편집 창: 넣기 → 시간·종류·글자 서식 → 되돌리기 → 완료', (tester) async {
    final result = await _open(tester, const []);
    await tester.tap(find.text('시계'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('카운트다운').last);
    await tester.pumpAndSettle();
    PageClockElement now() =>
        tester.widget<PageCanvas>(find.byType(PageCanvas).first).elements.single
            as PageClockElement;
    expect(now().spec.kind, PageClockKind.countdown);

    await tester.tap(find.widgetWithText(ChoiceChip, '3분'));
    await tester.pumpAndSettle();
    expect(now().spec.duration, 3 * 60);
    expect(find.byKey(const ValueKey('clock-design-minimal')), findsNothing);

    await tester.enterText(find.widgetWithText(TextField, '분'), '12');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(now().spec.duration, 12 * 60);

    // 리본 글자 서식은 시계 모양에.
    expect(now().look.bold, isTrue);
    await tester.tap(find.byIcon(Icons.format_bold_rounded));
    await tester.pumpAndSettle();
    expect(now().look.bold, isFalse);
    await tester.tap(find.byTooltip(RegExp('^되돌리기')).first);
    await tester.pumpAndSettle();
    expect(now().look.bold, isTrue);

    await tester.tap(find.byType(DropdownButtonFormField<PageClockKind>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('시각까지 남은 시간').last);
    await tester.pumpAndSettle();
    expect(now().spec.kind, PageClockKind.until);
    expect(find.widgetWithText(TextField, '시 (0~23)'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, '분 (0~59)'), '99');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(now().spec.target, 11 * 60 + 59);

    await tester.tap(find.text('확인'));
    await tester.pumpAndSettle();
    expect(result.value!.elements.single, isA<PageClockElement>());
    expect(result.value!.name, '시각까지 남은 시간');
  });

  // CLOCK_LAYER_OUT=폴더 면 발표 창 레이어 HTML·글자 그림과 앱이 그린 dart.png 를 써 둔다 —
  // 브라우저로 열어 두 그림(미리보기 = 발표 창)이 같은지 본다. 시각은 2026-01-04 13:05:09 로 고정한다.
  testWidgets('글자 그림(atlas)에 쓸 글자가 모두 있고 모든 디자인이 그려진다', (tester) async {
    await tester.runAsync(() async {
      await (FontLoader(
        'Pretendard',
      )..addFont(rootBundle.load('assets/fonts/Pretendard-Bold.ttf'))).load();
      final out = Platform.environment['CLOCK_LAYER_OUT'];
      final entries = <Map<String, dynamic>>[];
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder)
        ..drawColor(_style.backgroundColor, BlendMode.src);
      final at = DateTime(2026, 1, 4, 13, 5, 9);
      const elapsed = Duration(seconds: 100);
      const specs = [
        PageClockSpec(showSeconds: true),
        PageClockSpec(kind: PageClockKind.countdown),
        PageClockSpec(kind: PageClockKind.until, target: 13 * 60 + 30),
      ];
      for (final (i, design) in PageClockDesign.values.indexed) {
        for (final (j, base) in specs.indexed) {
          final spec = base.copyWith(design: design);
          if (spec.design != design) continue; // 시계 전용 디자인
          final rowHeight = 0.99 / PageClockDesign.values.length;
          final e = PageClockElement(
            id: '$i-$j',
            rect: Rect.fromLTWH(
              0.02 + j * 0.33,
              0.005 + i * rowHeight,
              0.3,
              rowHeight - 0.005,
            ),
            spec: spec,
            look: PageClockElement.defaultLook.copyWith(
              fontSize: 50,
              align: [TextAlign.left, TextAlign.center, TextAlign.right][j],
            ),
          );
          final glyphs = PageClockGlyphs(e, 2);
          final atlas = await glyphs.bakeAtlas();
          expect(atlas.cells.keys.toSet(), spec.alphabet.split('').toSet());
          final box = Size(e.rect.width * 1920, e.rect.height * 1080);
          canvas
            ..save()
            ..translate(e.rect.left * 1920, e.rect.top * 1080);
          glyphs.paint(
            canvas,
            box,
            spec.read(at, elapsed),
            spec,
            e.look.align,
            e.look.color,
          );
          canvas.restore();
          if (out != null) {
            final png = await atlas.image.toByteData(
              format: ui.ImageByteFormat.png,
            );
            final path = '$out/ov_c_$i$j.png';
            File(path).writeAsBytesSync(png!.buffer.asUint8List());
            entries.add({
              'atlas': path,
              'cells': atlas.cells,
              'pad': atlas.pad,
              'height': glyphs.height,
              ...spec.toJson(),
              'accent': colorToHex(spec.effectiveAccent),
              'ink': colorToHex(e.look.color),
              'rect': [e.rect.left, e.rect.top, e.rect.width, e.rect.height],
              'rot': e.rot,
              'align': e.look.align.name,
              'accumulated': elapsed.inMilliseconds,
              'since': null,
            });
          }
          atlas.image.dispose();
          glyphs.dispose();
        }
      }
      final image = await recorder.endRecording().toImage(1920, 1080);
      if (out != null) {
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        File('$out/dart.png').writeAsBytesSync(png!.buffer.asUint8List());
        final json = const SlideBackdrop(videoPath: null, dim: 0)
            .withOverlay('$out/page.png', clocks: entries)
            .toPageJson(_style, windows: false);
        File('$out/layer.html').writeAsStringSync(json['html'] as String);
      }
      image.dispose();
    });
  });
}
