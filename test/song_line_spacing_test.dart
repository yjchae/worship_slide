import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:worship_slides/src/features/praise/data/export_style_store.dart';
import 'package:worship_slides/src/features/praise/domain/export_style.dart';
import 'package:worship_slides/src/features/praise/presentation/slide_page_data.dart';
import 'package:worship_slides/src/features/praise/presentation/slide_render_view.dart';
import 'package:worship_slides/src/features/praise/presentation/slide_text_layout.dart';

ExportStyle _style([Map<String, dynamic> extra = const {}]) =>
    ExportStyle.fromJson({'font_size': 30, 'bible_font_size': 30, ...extra});

SlidePageData _page(Map<String, dynamic> style, {bool isBible = false}) =>
    SlidePageData(
      mainText: '1 은혜',
      englishText: '1 Grace',
      extraText: '1 Kasih',
      isBible: isBible,
      pageIndex: 0,
      totalPages: 1,
      style: _style(style),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('저장 왕복·기본값·범위', () {
    final s = _style().copyWith(songLineSpacing: 1.5, songBlockGap: 0.9);
    final back = ExportStyle.fromJson(
      jsonDecode(jsonEncode(s.toJson())) as Map<String, dynamic>,
    );
    expect((back.songLineSpacing, back.songBlockGap), (1.5, 0.9));
    expect((_style().songLineSpacing, _style().songBlockGap), (1.0, 0.4));
    expect(_style({'song_line_spacing': 9}).songLineSpacing, 2.0);
    expect(_style({'song_block_gap': 9}).songBlockGap, 2.0);
    expect(_style({'song_block_gap': -1}).songBlockGap, 0.0);
    expect(_style({'song_block_gap': 'x'}).songBlockGap, 0.4);
  });

  test('ExportStyleStore 에서도 유지', () async {
    final temp = await Directory.systemTemp.createTemp('song_spacing');
    addTearDown(() => temp.delete(recursive: true));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => temp.path,
        );
    final store = ExportStyleStore();
    await store.save(_style().copyWith(songLineSpacing: 1.5, songBlockGap: 0));
    final loaded = (await store.load())!;
    expect((loaded.songLineSpacing, loaded.songBlockGap), (1.5, 0.0));
  });

  test('넘침 측정: 틈은 본문 크기 × 값 만큼, 캐시도 따로, 성경은 그대로', () {
    double ratio(double gap, {bool isBible = false}) =>
        SlideTextLayout.cachedOverflowRatio(
          _page({'song_block_gap': gap}, isBible: isBible),
        );
    // 보조·추가 두 블록 × 30pt × 1.0, 상자 높이 388.8pt.
    expect(ratio(1.4) - ratio(0.4), closeTo(60 / 388.8, 1e-3));
    expect(ratio(1.4, isBible: true), ratio(0.4, isBible: true));
    expect(
      SlideTextLayout.cachedOverflowRatio(_page({'song_line_spacing': 1.5})),
      greaterThan(ratio(0.4)),
    );
  });

  testWidgets('미리보기: 언어 사이 틈과 줄 높이가 값대로 그려진다', (tester) async {
    // 960x540 → 1pt = 1px.
    Future<List<Rect>> rects(Map<String, dynamic> style) async {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: SizedBox(
              width: 960,
              height: 540,
              child: SlideRenderView(data: _page(style)),
            ),
          ),
        ),
      );
      return [
        for (final t in ['은\u2060혜', 'Grace', 'Kasih'])
          tester.getRect(find.textContaining(t, findRichText: true)),
      ];
    }

    for (final gap in [0.0, 0.4, 1.0]) {
      final r = await rects({'song_block_gap': gap});
      expect(r[1].top - r[0].bottom, closeTo(30 * gap, 0.01));
      expect(r[2].top - r[1].bottom, closeTo(30 * gap, 0.01));
    }
    final base = await rects({});
    final wide = await rects({'song_line_spacing': 1.6});
    expect(wide[0].height / base[0].height, closeTo(1.6, 0.05));
  });
}
